import KettuKit
import SwiftUI
import UIKit

/// Full-screen native VideoToolbox Remote Desktop viewer for a paired desktop host.
struct RemoteDesktopView: View {
  let host: HostModel
  let onClose: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var stream: RemoteDesktopStream
  @State private var touchMode: RemoteDesktopTouchMode = .platformDefault
  @State private var viewport = RemoteDesktopViewport()
  @State private var toolbarCollapsed = false
  @State private var imeBarVisible = false
  @State private var orientationToken = UUID()

  init(host: HostModel, onClose: @escaping () -> Void) {
    self.host = host
    self.onClose = onClose
    _stream = State(initialValue: RemoteDesktopStream(host: host))
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      RemoteDesktopCanvasView(
        stream: stream,
        touchMode: touchMode,
        pictureSize: stream.pictureSize,
        fallbackImage: stream.fallbackImage,
        usingJpegFallback: stream.usingJpegFallback,
        cursor: stream.cursor,
        canControl: stream.canControl,
        hasStickyModifiers: stream.stickyModifiers.hasActiveModifiers,
        viewport: $viewport
      )
      .ignoresSafeArea()

      if !stream.hasRenderedFrame || stream.phase.isEnded || !stream.connectionState.isConnected {
        stateOverlay
      }

      VStack(spacing: 8) {
        topHUD
        bannersStack
        Spacer(minLength: 0)
        RemoteDesktopToolbar(
          stream: stream,
          touchMode: $touchMode,
          collapsed: $toolbarCollapsed,
          imeBarVisible: $imeBarVisible,
          viewport: $viewport,
          onDisconnect: disconnectAndClose
        )
      }
      .padding(.top, 4)
    }
    .preferredColorScheme(.dark)
    .statusBarHidden(true)
    .kettuVerticalBarDisabled()
    .onAppear {
      OrientationLock.allowLandscape(orientationToken)
      UIApplication.shared.isIdleTimerDisabled = true
      stream.start()
      stream.setSceneActive(scenePhase == .active)
    }
    .onDisappear {
      stream.stop()
      UIApplication.shared.isIdleTimerDisabled = false
      OrientationLock.disallowLandscape(orientationToken)
    }
    .onChange(of: scenePhase) { _, next in
      stream.setSceneActive(next == .active)
    }
  }

  // MARK: - Top Compact HUD

  private var topHUD: some View {
    HStack(spacing: 8) {
      hostStatusChip

      Spacer(minLength: 4)

      if stream.displays.count > 1 {
        displaySwitcherChip
      }

      touchModeChip
    }
    .padding(.horizontal, 12)
  }

  private var hostStatusChip: some View {
    HStack(spacing: 7) {
      Circle()
        .fill(connectionDotColor)
        .frame(width: 7.5, height: 7.5)
      VStack(alignment: .leading, spacing: 0.5) {
        Text(verbatim: host.displayName)
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(.white)
          .lineLimit(1)
        if let metricsLine {
          Text(verbatim: metricsLine)
            .font(Typography.mono(10.5, relativeTo: .caption2))
            .foregroundStyle(.white.opacity(0.72))
            .lineLimit(1)
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .kettuGlass(in: Capsule(), interactive: false, fallback: .darkOverlay)
  }

  private var displaySwitcherChip: some View {
    let total = stream.displays.count
    let activePos = (stream.displays.firstIndex { $0.index == stream.activeDisplayIndex } ?? 0) + 1
    return Menu {
      ForEach(stream.displays) { display in
        Button {
          stream.selectDisplay(display.index)
        } label: {
          let label = display.name.isEmpty ? String(localized: "Display \(display.index + 1)") : display.name
          let res = display.width > 0 && display.height > 0 ? " (\(display.width)×\(display.height))" : ""
          if display.index == stream.activeDisplayIndex {
            Label("\(label)\(res)", image: .check)
          } else {
            Text(verbatim: "\(label)\(res)")
          }
        }
      }
    } label: {
      HStack(spacing: 5) {
        if stream.isSwitchingDisplay {
          ProgressView().controlSize(.mini).tint(.white)
        } else {
          Image(icon: .computer)
            .font(Typography.icon(12.5, .medium))
        }
        Text("Display \(activePos)/\(total)")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .monospacedDigit()
      }
      .foregroundStyle(.white.opacity(0.95))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
    }
    .menuOrder(.fixed)
  }

  private var touchModeChip: some View {
    Button {
      touchMode = touchMode == .trackpad ? .direct : .trackpad
    } label: {
      HStack(spacing: 4) {
        Image(icon: touchMode == .trackpad ? .cursor : .hand)
          .font(Typography.icon(12, .medium))
        Text(touchMode == .trackpad ? "Trackpad" : "Direct")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
      }
      .foregroundStyle(.white.opacity(0.95))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Touch mode")
    .accessibilityValue(touchMode == .trackpad ? String(localized: "Trackpad") : String(localized: "Direct"))
  }

  // MARK: - Read-Only Takeover & Host Notice Banners

  @ViewBuilder private var bannersStack: some View {
    VStack(spacing: 6) {
      if stream.mode == .view, stream.viewerId != nil, !stream.phase.isEnded {
        readOnlyBanner
          .transition(.move(edge: .top).combined(with: .opacity))
      }

      if let notice = stream.notice {
        noticeBanner(notice)
          .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 12)
    .animation(.snappy(duration: 0.24), value: stream.mode)
    .animation(.snappy(duration: 0.24), value: stream.activeController?.viewerId)
    .animation(.snappy(duration: 0.24), value: stream.notice?.id)
  }

  private var readOnlyBanner: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return HStack(spacing: 10) {
      Image(icon: .eye)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(Palette.paneYou)

      Group {
        if let controller = stream.activeController, stream.controlledByAnotherDevice {
          let name = controller.deviceName.isEmpty ? String(localized: "Another device") : controller.deviceName
          Text("Currently viewing read-only · \(name) is controlling")
        } else {
          Text("Currently viewing read-only")
        }
      }
      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
      .foregroundStyle(.white.opacity(0.95))
      .lineLimit(2)
      .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        if stream.controlledByAnotherDevice {
          stream.takeOver()
        } else {
          stream.setTouchLocked(false)
        }
      } label: {
        HStack(spacing: 5) {
          if stream.isTakingOver {
            ProgressView().controlSize(.mini).tint(.white)
          }
          Text(stream.controlledByAnotherDevice ? "Take Over" : "Control")
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Palette.paneYou, in: Capsule())
      }
      .buttonStyle(.plain)
      .disabled(stream.isTakingOver)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .kettuGlass(in: shape, interactive: true, tint: Palette.paneYou.opacity(0.18), fallback: .darkOverlay)
    .overlay(shape.strokeBorder(Palette.paneYou.opacity(0.55), lineWidth: 0.8))
  }

  private func noticeBanner(_ notice: RemoteDesktopStream.Notice) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let accent = Color(red: 0.96, green: 0.72, blue: 0.22)
    return HStack(spacing: 10) {
      Image(icon: .alert)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(accent)

      Text(verbatim: noticeText(notice))
        .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
        .foregroundStyle(.white.opacity(0.95))
        .lineLimit(3)
        .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        stream.dismissNotice()
      } label: {
        Image(icon: .close)
          .font(Typography.icon(12, .semibold))
          .foregroundStyle(.white.opacity(0.75))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Dismiss notice")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .kettuGlass(in: shape, interactive: false, tint: accent.opacity(0.16), fallback: .darkOverlay)
    .overlay(shape.strokeBorder(accent.opacity(0.55), lineWidth: 0.8))
  }

  // MARK: - Connection / Ended Overlay

  @ViewBuilder private var stateOverlay: some View {
    let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    VStack(spacing: 12) {
      if !stream.connectionState.isConnected {
        ProgressView().tint(.white)
        Text(verbatim: host.statusLabel)
          .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(.white)
          .multilineTextAlignment(.center)
      } else {
        switch stream.phase {
        case .connecting:
          ProgressView().tint(.white)
          Text("Connecting to \(host.displayName)…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .paused:
          Image(icon: .pause)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text("Stream paused")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)

        case .live:
          EmptyView()

        case .closed(let reason, _):
          Image(icon: .unavailable)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text(verbatim: closeReasonText(reason))
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
          endedButtons

        case .failed(let message):
          Image(icon: .alertCircle)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(Palette.dangerStrong)
          Text(verbatim: message.isEmpty ? String(localized: "Unable to open remote desktop.") : message)
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
          endedButtons
        }
      }
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 18)
    .frame(maxWidth: 300)
    .kettuGlass(in: cardShape, interactive: false, fallback: .darkOverlay)
  }

  private var endedButtons: some View {
    HStack(spacing: 10) {
      Button("Close") {
        disconnectAndClose()
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(.white.opacity(0.9))
      .padding(.horizontal, 16)
      .frame(height: 36)
      .background(Color.white.opacity(0.14), in: Capsule())
      .buttonStyle(.plain)

      Button("Reconnect") {
        stream.reconnect()
      }
      .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .frame(height: 36)
      .background(Palette.switchOn, in: Capsule())
      .buttonStyle(.plain)
    }
    .padding(.top, 4)
  }

  // MARK: - Helpers

  private var connectionDotColor: Color {
    if !stream.connectionState.isConnected { return Palette.limitWarn }
    switch stream.phase {
    case .live: return Palette.online
    case .connecting, .paused: return Palette.limitWarn
    case .closed, .failed: return Palette.dangerStrong
    }
  }

  private var metricsLine: String? {
    var parts: [String] = []
    if let size = stream.pictureSize, size.width > 0, size.height > 0 {
      parts.append("\(Int(size.width))×\(Int(size.height))")
    }
    if let ms = stream.averageDecodeMs {
      parts.append(String(format: "%.0f ms", max(1, ms.rounded())))
    } else if stream.phase == .connecting {
      parts.append(String(localized: "Connecting…"))
    }
    if stream.usingJpegFallback {
      parts.append("JPEG")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private func noticeText(_ notice: RemoteDesktopStream.Notice) -> String {
    switch notice.code {
    case .uipiBlocked:
      if !notice.message.isEmpty { return notice.message }
      return String(
        localized: "An elevated administrator window is blocking remote input on \(host.displayName)."
      )
    case .permissionLost:
      if !notice.message.isEmpty { return notice.message }
      return String(
        localized: "Screen Recording or Accessibility permission was revoked on \(host.displayName)."
      )
    case .encoderFallback:
      if !notice.message.isEmpty { return notice.message }
      return String(localized: "Switched to compatibility video mode.")
    case .unknown:
      return notice.message
    }
  }

  private func closeReasonText(_ reason: RemoteDesktopCloseReason) -> String {
    switch reason {
    case .hostDisconnected:
      String(localized: "Disconnected from \(host.displayName).")
    case .kickedByOwner:
      String(localized: "Session was ended on \(host.displayName).")
    case .pluginStopped:
      String(localized: "Remote desktop stopped on \(host.displayName).")
    case .disabled:
      String(localized: "Remote desktop was turned off on \(host.displayName).")
    case .unknown:
      String(localized: "Remote desktop session ended.")
    }
  }

  private func disconnectAndClose() {
    stream.stop()
    onClose()
  }
}
