import KettuKit
import SwiftUI

/// Drives a low-overhead live clock for prompt cache countdowns: zero timers when there is no
/// fixed expiry or once it has expired, coarse ticks above 5 minutes, and 1-second ticks during
/// the final 5-minute countdown.
struct PromptCacheClock<Content: View>: View {
  let expiry: CacheExpiry?
  @ViewBuilder let content: (Double) -> Content
  @State private var nowMs = Date.now.timeIntervalSince1970 * 1000

  var body: some View {
    content(nowMs)
      .task(id: expiry) {
        nowMs = Date.now.timeIntervalSince1970 * 1000
        guard let expiry else { return }
        while !Task.isCancelled {
          let current = Date.now.timeIntervalSince1970 * 1000
          nowMs = current
          guard let waitMs = expiry.nextTickDelayMs(now: current) else { break }
          do {
            try await Task.sleep(for: .milliseconds(Int64(waitMs.rounded(.up))))
          } catch {
            break
          }
        }
      }
  }
}

/// Compact prompt cache indicator in the composer tray beside the context pie: shows hit rate,
/// live TTL countdown when a fixed retention applies, or expired state, and opens Session info on
/// tap. Steps down cleanly on narrow screens via `ViewThatFits` without crowding sibling controls.
struct CacheTrayIndicator: View {
  let snapshot: PromptCacheSnapshot
  let running: Bool
  let openInfo: () -> Void

  var body: some View {
    if snapshot.hasAnyData {
      PromptCacheClock(expiry: snapshot.expiry) { nowMs in
        indicatorButton(nowMs: nowMs)
      }
    }
  }

  private func indicatorButton(nowMs: Double) -> some View {
    let expiry = snapshot.expiry
    let hit = snapshot.hit
    let drop = snapshot.drop
    let phase = expiry?.phase(now: nowMs)
    let expired = phase == .expired
    let icon: ImageResource = expiry != nil ? .timer : .database
    let warn =
      if expired {
        !running
      } else {
        !running && (phase == .ending || drop != nil)
      }

    return Button(action: openInfo) {
      ViewThatFits(in: .horizontal) {
        if let expiry {
          if expired {
            pill(icon: icon, text: Text("Cache expired"), warn: warn).fixedSize()
            pill(icon: icon, text: Text("Expired"), warn: warn).fixedSize()
            pill(icon: icon, text: Text("Expired"), warn: warn)
          } else {
            let rawTime = PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs))
            let timeText = expiry.estimate ? "~\(rawTime)" : rawTime
            if let hit {
              pill(icon: icon, text: Text("Cache \(hit.percent)% \u{00B7} \(timeText)"), warn: warn).fixedSize()
              pill(icon: icon, text: Text(verbatim: "\(hit.percent)% \u{00B7} \(timeText)"), warn: warn).fixedSize()
              pill(
                icon: icon,
                text: Text(verbatim: phase == .ending ? timeText : "\(hit.percent)%"),
                warn: warn
              )
              .fixedSize()
              pill(icon: icon, text: Text(verbatim: phase == .ending ? timeText : "\(hit.percent)%"), warn: warn)
            } else {
              pill(icon: icon, text: Text("Cache \(timeText)"), warn: warn).fixedSize()
              pill(icon: icon, text: Text(verbatim: timeText), warn: warn).fixedSize()
              pill(icon: icon, text: Text(verbatim: timeText), warn: warn)
            }
          }
        } else if let hit {
          pill(icon: icon, text: Text("Cache \(hit.percent)%"), warn: warn).fixedSize()
          pill(icon: icon, text: Text(verbatim: "\(hit.percent)%"), warn: warn).fixedSize()
          pill(icon: icon, text: Text(verbatim: "\(hit.percent)%"), warn: warn)
        }
      }
      .frame(minHeight: 34)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel(nowMs: nowMs))
    .accessibilityHint(Text("Opens prompt cache and context details"))
  }

  private func pill(icon: ImageResource, text: Text, warn: Bool) -> some View {
    HStack(spacing: 4) {
      Image(icon: icon)
        .font(Typography.icon(11.5))
        .foregroundStyle(warn ? Palette.warning : Palette.ink3)
      text
        .font(.system(size: 11.5, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(warn ? Palette.warning : Palette.ink2)
        .lineLimit(1)
    }
    .padding(.horizontal, 7)
    .frame(height: 22)
    .background(warn ? Palette.warningTint : Palette.selected, in: Capsule())
  }

  private func accessibilityLabel(nowMs: Double) -> Text {
    if let expiry = snapshot.expiry {
      let phase = expiry.phase(now: nowMs)
      if phase == .expired {
        let status = expiry.estimate ? String(localized: "Probably expired") : String(localized: "Expired")
        return Text("Prompt cache: \(status)")
      }
      let rawTime = PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs))
      let timeText = expiry.estimate ? "~\(rawTime)" : rawTime
      if let hit = snapshot.hit {
        let hitAndTime = String(localized: "\(hit.percent)% hit \u{00B7} \(timeText)")
        return Text("Prompt cache: \(hitAndTime)")
      }
      return Text("Prompt cache: \(timeText)")
    }
    if let hit = snapshot.hit {
      return Text("Prompt cache: \(hit.percent)% hit")
    }
    return Text("Prompt cache")
  }
}

/// Over the composer once a message is typed on an expired cache: what the next message costs,
/// and a cross that puts it away.
struct CacheExpiredPop: View {
  let tokens: Int
  var estimate = false
  let close: () -> Void

  var body: some View {
    ComposerPop(
      icon: .timer,
      tint: Palette.warning,
      title: estimate ? Text("Prompt cache probably expired") : Text("Prompt cache expired"),
      text: estimate
        ? Text(
          "If it has expired, the next message reads about \(UsageFormat.count(tokens)) tokens again at full price.")
        : Text("The next message reads about \(UsageFormat.count(tokens)) tokens again at full price."),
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
