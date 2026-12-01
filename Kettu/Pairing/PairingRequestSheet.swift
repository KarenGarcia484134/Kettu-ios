import KettuKit
import SwiftUI

/// Read-only notice when a device of the owner's account asks to join a host.
/// Approval and rejection are enforced on the host computer itself rather than remotely.
struct PairingRequestSheet: View {
  let card: PairingRequests.Card
  @Environment(AppModel.self) private var app

  private var hosts: [HostModel] { card.requests.compactMap { app.host($0.hostId) } }

  var body: some View {
    VStack(spacing: 0) {
      mark.padding(.top, 26)
      title
        .font(Typography.scaled(19, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 12)
      HStack(spacing: 8) {
        Text(verbatim: about).lineLimit(1)
        Text(verbatim: "·")
        RequestCountdown(expiresAt: card.expiresAt)
      }
      .font(Typography.scaled(14, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 3)
      .padding(.horizontal, 24)

      PairCodeDigits(code: card.code, dim: !card.confirmed)
        .padding(.top, 16)
        .padding(.horizontal, 20)

      Text(hostOnlyMessage)
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.top, 14)

      Spacer(minLength: 16)
      Button("Dismiss") {
        app.pairingRequests.dismiss(card)
      }
      .buttonStyle(.secondary(.large, fill: true))
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    .frame(maxWidth: .infinity)
    .animation(.easeInOut(duration: 0.25), value: card.confirmed)
    .task(id: card.expiresAt) {
      let left = card.expiresAt / 1000 - Date.now.timeIntervalSince1970
      if left > 0 { try? await Task.sleep(for: .seconds(left)) }
      app.pairingRequests.expire()
    }
  }

  private var hostOnlyMessage: String {
    if hosts.count == 1, let host = hosts.first {
      return String(
        localized:
          "Approve or decline this request directly on \(host.displayName). New devices can only be approved on the computer itself."
      )
    }
    return String(
      localized:
        "Approve or decline this request directly on each computer. New devices can only be approved on the computer itself."
    )
  }

  @ViewBuilder private var mark: some View {
    if hosts.count > 1 {
      HStack(spacing: -10) {
        ForEach(hosts.prefix(4)) { host in
          MarkTile(size: .regular) { HostIcon(host.info, size: 20).foregroundStyle(Palette.ink2) }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.card, lineWidth: 2))
        }
      }
    } else if let host = hosts.first {
      MarkTile(size: .large) { HostIcon(host.info, size: 26).foregroundStyle(Palette.ink2) }
    }
  }

  private var title: Text {
    let device = card.device.name
    if hosts.count == 1, let host = hosts.first {
      return Text("\(device) wants to connect to \(host.displayName)")
    }
    let names = hosts.map(\.displayName).formatted(.list(type: .and))
    return Text("\(device) wants to connect to \(names)")
  }

  /// "iPhone 17 · iOS 26.1 · asked 9:14".
  private var about: String {
    let device = card.device
    let asked = Date(timeIntervalSince1970: card.startedAt / 1000).formatted(date: .omitted, time: .shortened)
    let platform = DevicePlatform.name(device.platform)
    let parts = [device.model.isEmpty ? nil : device.model, platform.isEmpty ? nil : platform]
    return (parts.compactMap { $0 } + [String(localized: "asked \(asked)")]).joined(separator: " · ")
  }
}

/// The six digits in two groups of three on a gray block, gray while they cannot be confirmed yet;
/// dashes until they are there.
struct PairCodeDigits: View {
  let code: String?
  var dim = false
  var size: CGFloat = 44

  var body: some View {
    let digits = code ?? "------"
    HStack(spacing: size * 0.36) {
      Text(verbatim: String(digits.prefix(3)))
      Text(verbatim: String(digits.suffix(3)))
    }
    .font(Typography.mono(size, relativeTo: .largeTitle).weight(.semibold))
    .kerning(size * 0.04)
    .foregroundStyle(dim || code == nil ? Palette.faint : Palette.ink)
    .contentTransition(.numericText())
    .frame(maxWidth: .infinity)
    .padding(.vertical, size * 0.45)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: digits.map(String.init).joined(separator: " ")))
  }
}

/// How long a request has left, as "1:42".
struct RequestCountdown: View {
  let expiresAt: Double

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let left = max(0, expiresAt / 1000 - context.date.timeIntervalSince1970)
      Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
        .monospacedDigit()
        .accessibilityLabel(Text("Expires in \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))"))
    }
  }
}

extension View {
  /// The sheet of the request in front, over every page, while any waits.
  func pairingRequestSheet(_ requests: PairingRequests) -> some View {
    sheet(
      item: Binding(
        get: { requests.front },
        set: { next in
          if next == nil, let front = requests.front { requests.dismiss(front) }
        })
    ) { card in
      PairingRequestSheet(card: card)
        .presentationDetents([.height(card.requests.count > 1 ? 420 : 400)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.card)
    }
  }
}
