import KettuKit
import SwiftUI

/// The prompt cache in the tray: nothing while it is warm, its last minutes counted down, then
/// Expired, in the warning orange.
struct CacheTrayTimer: View {
  let expiry: CacheExpiry

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      switch expiry.phase(now: now) {
      case .ending:
        HStack(spacing: 4) {
          Image(icon: .timer).font(Typography.icon(12))
          Text(verbatim: CacheTrayTimer.left((expiry.expiresAt ?? now) - now)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(Palette.warning)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Prompt cache ends soon"))
      case .expired where !expiry.estimate:
        HStack(spacing: 4) {
          Image(icon: .timer).font(Typography.icon(12))
          Text("Expired").lineLimit(1)
        }
        .foregroundStyle(Palette.warning)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Prompt cache expired"))
      default:
        EmptyView()
      }
    }
  }

  /// "4:12" in minutes and seconds.
  static func left(_ ms: Double) -> String {
    let seconds = max(0, Int((ms / 1000).rounded(.up)))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }
}

/// Over the composer once a message is typed on an expired cache: what the next message costs,
/// and a cross that puts it away.
struct CacheExpiredPop: View {
  let tokens: Int
  let close: () -> Void

  var body: some View {
    ComposerPop(
      icon: .timer, tint: Palette.warning, title: Text("Prompt cache expired"),
      text: Text("The next message reads about \(UsageFormat.count(tokens)) tokens again at full price."),
      close: close)
  }
}

/// A note over the bottom of a session's page: an icon in its color, a title and a line, and a
/// cross that puts it away.
struct ComposerPop: View {
  let icon: ImageResource
  let tint: Color
  var title: Text?
  let text: Text
  let close: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(icon: icon).font(Typography.icon(17)).foregroundStyle(tint).padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        if let title { title.font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink) }
        text
          .font(.system(size: 13.5))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Button(action: close) {
        Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
      .padding(-6)
    }
    .padding(14)
    .frame(maxWidth: 300, alignment: .leading)
    .raised(.popover, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
  }
}

/// A request of the session's that failed, over the composer or the dock where it was made: why,
/// and for a message that did not go, that it is back in the box.
struct FailurePop: View {
  let failure: ActionFailure
  let close: () -> Void

  var body: some View {
    ComposerPop(
      icon: .alert, tint: Palette.dangerStrong, title: failure.notSent ? Text("Message not sent") : nil,
      text: Text(verbatim: failure.words), close: close
    )
    .task(id: failure.id) {
      AccessibilityNotification.Announcement(
        failure.notSent ? String(localized: "Message not sent. \(failure.words)") : failure.words
      ).post()
    }
  }
}
