import KettuKit
import SwiftUI

/// Whether the header over a Bot's chat is drawn in: while the user reads further up or types. A
/// class of its own, so a flip redraws the header and not the thread under it.
@MainActor @Observable
final class BotHeaderState {
  private(set) var tight = false
  /// How much lower the header ends when it is not drawn in.
  var lift: CGFloat = 0
  @ObservationIgnored private var away = false
  @ObservationIgnored private var atTop = false
  @ObservationIgnored private var typing = false

  /// `atTop` is where the thread begins: nothing lies under the header there, so it has all its room.
  func setAway(_ next: Bool, atTop: Bool) {
    away = next
    self.atTop = atTop
    settle()
  }

  func setTyping(_ next: Bool) {
    typing = next
    settle()
  }

  private func settle() {
    let next = (away || typing) && !atTop
    if tight != next { tight = next }
  }

  static func motion(calm: Bool) -> Animation {
    calm ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.24)
  }
}

extension EnvironmentValues {
  /// The header over a Bot's chat, for what floats under it.
  @Entry var botHeader: BotHeaderState?
}

/// Keeps what floats at the top of a Bot's chat right under the header: it moves up when the header
/// is drawn in. The modifier alone reads the header, so the thread is not drawn again for it.
private struct UnderBotHeader: ViewModifier {
  /// Grows up to the header rather than moving there.
  let grows: Bool
  @Environment(\.botHeader) private var header
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    let tight = header?.tight ?? false
    let lift = tight ? header?.lift ?? 0 : 0
    content
      .padding(.top, grows ? -lift : 0)
      .offset(y: grows ? 0 : -lift)
      .animation(BotHeaderState.motion(calm: reduceMotion), value: tight)
  }
}

extension View {
  func underBotHeader(grows: Bool = false) -> some View { modifier(UnderBotHeader(grows: grows)) }
}

/// The top of a Bot's chat (`.bhd`): its picture, moving with what it does, over its name and one
/// line of state, all of which open About. It starts level with the bar's buttons and the thread
/// fades out under it. Drawn in, the picture is half as big and the thread shows 64 points more.
/// The room it holds over the thread stays the same, so nothing jumps.
struct BotChatHeader: View {
  let bot: BotView
  let host: HostModel
  let line: BotStateLine
  let state: BotHeaderState
  let open: () -> Void

  /// How far the navigation bar reaches below the screen's own safe area.
  @State private var barHeight: CGFloat = 44
  @ScaledMetric(relativeTo: .headline) private var nameHeight: CGFloat = 23
  @ScaledMetric(relativeTo: .footnote) private var lineHeight: CGFloat = 18
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize

  private static let picture: CGFloat = 72

  private var tallHeight: CGFloat { Self.picture + 6 + nameHeight + lineHeight }
  private var tightHeight: CGFloat { Self.picture / 2 + 5 + nameHeight * 0.76 }

  var body: some View {
    let tight = state.tight
    Color.clear
      .frame(height: max(0, tallHeight + 13 - barHeight))
      .frame(maxWidth: .infinity)
      .onGeometryChange(for: CGFloat.self) {
        $0.frame(in: .global).minY
      } action: { top in
        let next = max(0, min(top - Self.screenTop, 80))
        if abs(next - barHeight) > 0.5 { barHeight = next }
      }
      .overlay(alignment: .top) {
        ZStack(alignment: .top) {
          ground(tight ? tightHeight + 16 : tallHeight + 31)
          face(tight)
        }
        .offset(y: -barHeight)
        .animation(BotHeaderState.motion(calm: reduceMotion), value: tight)
      }
      .onChange(of: tallHeight - tightHeight, initial: true) { _, less in state.lift = less - 1 }
  }

  /// The page's own colour behind the header, up over the status bar, thinning out at its end.
  private func ground(_ height: CGFloat) -> some View {
    VStack(spacing: 0) {
      Palette.app
      LinearGradient(colors: [Palette.app, Palette.app.opacity(0)], startPoint: .top, endPoint: .bottom)
        .frame(height: 24)
    }
    .frame(height: height + 200)
    .padding(.top, -200)
    .frame(height: height, alignment: .top)
    .allowsHitTesting(false)
  }

  private func face(_ tight: Bool) -> some View {
    let picture = BotAvatarView(
      avatar: bot.avatar, size: Self.picture, status: bot.status, unread: bot.unread, isPrivate: bot.isPrivate,
      offline: !host.state.isConnected, host: host, botId: bot.id, fallbackName: bot.name, ground: Palette.app,
      showStatusDot: false)
    return Button(action: open) {
      VStack(spacing: 0) {
        picture
          .faceHead(FaceFlight.key(host, bot.id), picture)
          .scaleEffect(tight ? 0.5 : 1, anchor: .top)
        HStack(spacing: 1) {
          Text(verbatim: bot.name)
            .font(Typography.scaled(17.5, .semibold, relativeTo: .headline))
            .tracking(-0.35)
            .foregroundStyle(Palette.ink)
          Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
        }
        .lineLimit(1)
        .padding(.leading, 14)
        .frame(height: nameHeight)
        .scaleEffect(tight ? 0.76 : 1, anchor: .top)
        .padding(.top, 6)
        .offset(y: tight ? -(Self.picture / 2 + 1) : 0)
        BotStateText(line: line)
          .frame(height: lineHeight)
          .opacity(tight ? 0 : 1)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: 260)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(line.text.isEmpty ? Text(verbatim: bot.name) : Text(verbatim: "\(bot.name), \(line.text)"))
    .accessibilityHint("Opens what this Bot is and can do")
    .accessibilityAddTraits(.isButton)
  }

  /// The status bar's height, or the cutout's.
  private static var screenTop: CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.first { $0.activationState == .foregroundActive }?.keyWindow ?? scenes.first?.keyWindow
    return window?.safeAreaInsets.top ?? 0
  }
}

/// A Bot's line of state (`.bhd-s`): moving dots before work under way, orange when it waits.
struct BotStateText: View {
  let line: BotStateLine
  var size: CGFloat = 13.5

  var body: some View {
    HStack(spacing: 6) {
      if line.working { DotMatrix(phase: .chase, size: 12, tint: Palette.fox) }
      Text(verbatim: line.text)
        .font(Typography.scaled(size, relativeTo: .footnote))
        .foregroundStyle(line.warm ? Palette.att : Palette.ink3)
        .lineLimit(1)
    }
  }
}

// MARK: - What SessionScreen puts in its bar

/// The part of the header that lies under the navigation bar, which takes the touches there: a
/// clear button over the picture.
struct BotNavTitleView: View {
  let context: BotChatHeaderContext

  var body: some View {
    Button(action: context.onOpenAbout) {
      Color.clear.frame(width: 120, height: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHidden(true)
  }
}

/// The chats button at the bar's end, a blue dot on it while another chat has something new.
struct BotNavTrailingActions: View {
  let context: BotChatHeaderContext

  var body: some View {
    PopButton(items: context.chats) {
      Image(icon: .chat)
        .overlay(alignment: .topTrailing) {
          if context.hasNewElsewhere {
            Circle().fill(Palette.control).frame(width: 9, height: 9)
              .overlay(Circle().strokeBorder(Palette.app, lineWidth: 1.5).padding(-1.5))
              .offset(x: 4, y: -3)
          }
        }
    }
    .accessibilityLabel("Chats")
    .accessibilityValue(context.hasNewElsewhere ? Text("Something new") : Text(verbatim: ""))
  }
}
