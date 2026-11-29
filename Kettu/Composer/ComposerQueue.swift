import KettuKit
import SwiftUI

/// Messages sent while a turn runs, queued over the composer. Collapsed by default into a compact
/// single-row preview showing status, the first queued item's snippet, total count, and an expand
/// chevron; tapping or dragging up expands the full scrollable panel with per-row actions, Resume
/// when paused, and an explicit Collapse header. Expanding or collapsing never mutates the queue.
struct ComposerQueue: View {
  let model: SessionModel
  let queue: [QueuedPrompt]
  let paused: Bool
  let running: Bool
  @Binding var open: Bool
  /// Stable global top Y of the composer tray below this queue, used to bound expanded height
  /// without feedback loops.
  var composerTopY: CGFloat = 0
  /// Whether the composer field currently holds keyboard focus.
  var keyboardFocused: Bool = false
  @State private var selected: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let panelShape = UnevenRoundedRectangle(topLeadingRadius: 15, topTrailingRadius: 15, style: .continuous)

  private var maxListHeight: CGFloat {
    CGFloat(
      ComposerQueueLayout.expandedListMaxHeight(
        composerTopY: Double(composerTopY),
        keyboardFocused: keyboardFocused
      )
    )
  }

  var body: some View {
    Group {
      if open { panel } else { folded }
    }
    .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86), value: open)
    .onChange(of: queue.map(\.id)) { _, ids in
      if ids.isEmpty { open = false }
      if let selected, !ids.contains(selected) { self.selected = nil }
    }
  }

  // MARK: Collapsed Preview

  /// Compact single-row preview above the composer with no inline row actions; tapping or dragging
  /// up reveals the full queue panel.
  private var folded: some View {
    Button {
      open = true
    } label: {
      HStack(spacing: 8) {
        if paused {
          pausedBadge
        } else {
          Image(icon: .queue)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.ink3)
            .accessibilityHidden(true)
        }
        if let first = queue.first {
          QueueSnippetText(snippet: first.previewSnippet)
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("\(queue.count) queued")
          .font(.system(size: 12, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(Palette.ink3)
          .fixedSize()
        Image(icon: .chevronUp)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(Palette.ink3)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 38)
      .background(Palette.card, in: panelShape)
      .overlay(panelShape.strokeBorder(Palette.line, lineWidth: 0.5))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 14)
    .simultaneousGesture(
      DragGesture(minimumDistance: 12).onEnded { drag in
        if drag.translation.height < -16 { open = true }
      }
    )
    .transition(.opacity)
    .accessibilityElement(children: .combine)
    .accessibilityHint("Expands the queued messages")
  }

  private var pausedBadge: some View {
    HStack(spacing: 3) {
      Image(icon: .pause).font(Typography.icon(11))
      Text("Paused").font(.system(size: 11.5, weight: .semibold))
    }
    .foregroundStyle(Palette.warning)
    .padding(.horizontal, 6)
    .frame(height: 20)
    .background(Palette.warningTint, in: Capsule())
    .fixedSize()
  }

  // MARK: Expanded Panel

  private var panel: some View {
    VStack(spacing: 2) {
      panelHeader
      ViewThatFits(in: .vertical) {
        queueRows
        ScrollView {
          queueRows
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      .frame(maxHeight: maxListHeight)
    }
    .padding(4)
    .background(Palette.card, in: panelShape)
    .overlay(panelShape.strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 14)
    .transition(
      reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
  }

  /// Header bar with queue status/count, Resume when paused, and an explicit Collapse button.
  /// Downward swipe-to-collapse lives only on the header so scrolling inside the list is never intercepted.
  private var panelHeader: some View {
    HStack(spacing: 8) {
      if paused {
        pausedBadge
      } else {
        Image(icon: .queue)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.ink3)
          .accessibilityHidden(true)
      }
      Text("\(queue.count) queued")
        .monospacedDigit()
      Spacer(minLength: 4)
      if paused {
        Button("Resume") { model.resumeQueue() }
          .fontWeight(.medium)
          .foregroundStyle(Palette.control)
          .padding(.trailing, 6)
      }
      Button {
        open = false
      } label: {
        HStack(spacing: 3) {
          Text("Collapse")
          Image(icon: .chevronDown).font(Typography.icon(12, .semibold))
        }
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink2)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
      }
      .accessibilityLabel("Collapse")
    }
    .font(.system(size: 12.5, weight: .semibold))
    .foregroundStyle(Palette.ink3)
    .buttonStyle(.plain)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 12).onEnded { drag in
        if drag.translation.height > 20 { open = false }
      }
    )
  }

  private var queueRows: some View {
    VStack(spacing: 2) {
      ForEach(Array(queue.enumerated()), id: \.element.id) { index, item in
        QueueRow(
          number: index + 1, item: item, host: model.host, lifted: (selected ?? queue.first?.id) == item.id,
          canSendNow: running && item.isSendable, sendingNow: model.isSendingQueuedNow,
          select: { selected = item.id }, sendNow: { model.sendNow(item.id) }, edit: { model.edit(item) },
          remove: { model.unqueue(item.id) })
      }
    }
  }
}

/// Renders a resolved `QueuedPromptSnippet` with localized fallbacks for comment-only,
/// attachment-only, or empty items.
private struct QueueSnippetText: View {
  let snippet: QueuedPromptSnippet

  var body: some View {
    switch snippet {
    case .text(let value):
      Text(verbatim: value)
    case .comments(let count):
      Text("^[\(count) comment](inflect: true)")
    case .attachments(let count):
      Text("^[\(count) attachment](inflect: true)")
    case .empty:
      Text("Queued message")
    }
  }
}

/// A queued message: its number, its text, then Send now, Edit and Remove. A swipe left removes
/// it.
private struct QueueRow: View {
  let number: Int
  let item: QueuedPrompt
  let host: HostModel
  let lifted: Bool
  let canSendNow: Bool
  let sendingNow: Bool
  let select: () -> Void
  let sendNow: () -> Void
  let edit: () -> Void
  let remove: () -> Void
  @State private var dragX: CGFloat = 0

  var body: some View {
    HStack(spacing: 9) {
      Text(number, format: .number)
        .font(.system(size: 11, weight: .semibold).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .frame(width: 18, height: 18)
        .background(Palette.selected, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      VStack(alignment: .leading, spacing: 1) {
        QueueSnippetText(snippet: item.previewSnippet)
          .font(.system(size: 14.5))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.tail)
        // A prompt another session sent, or a report of one this session started, says whose it is;
        // so do Kettu's own, another device's and comments on passages.
        if let comments = item.comments {
          Text("\(comments.count) comments on passages").font(.caption).foregroundStyle(.tertiary)
        } else if item.kettu == true {
          Text("From Kettu").font(.caption).foregroundStyle(.tertiary)
        } else if item.from == nil, let device = item.device, device.name != host.deviceName {
          Text("From \(Text(verbatim: device.name).foregroundStyle(.secondary))").font(.caption)
            .foregroundStyle(.tertiary).lineLimit(1)
        }
        if let from = item.from {
          HStack(spacing: 4) {
            let sender = host.summary(from.sessionId)
            if let sender { AgentMark(sender.agentId, size: 10) }
            if let title = sender?.title ?? from.title {
              Text("From \(Text(verbatim: title).foregroundStyle(.secondary))").lineLimit(1)
            } else {
              Text("From another session")
            }
          }
          .font(.caption)
          .foregroundStyle(.tertiary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 2) {
        if canSendNow {
          action(.send, label: "Send now", primary: lifted, disabled: sendingNow, run: sendNow)
        }
        action(.edit, label: "Edit", run: edit)
        action(.close, label: "Remove", run: remove)
      }
    }
    .padding(.leading, 10)
    .padding(.trailing, 6)
    .frame(minHeight: 40)
    .background {
      if lifted {
        Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
    }
    .contentShape(Rectangle())
    .offset(x: dragX)
    .onTapGesture(perform: select)
    .simultaneousGesture(
      DragGesture(minimumDistance: 18)
        .onChanged { drag in
          if abs(drag.translation.width) > abs(drag.translation.height) * 1.2 {
            dragX = min(0, drag.translation.width)
          }
        }
        .onEnded { drag in
          let isHorizontal = abs(drag.translation.width) > abs(drag.translation.height) * 1.2
          if isHorizontal && drag.translation.width < -90 {
            withAnimation(.easeOut(duration: 0.18)) { dragX = -400 }
            remove()
          } else if dragX != 0 {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { dragX = 0 }
          }
        }
    )
    .animation(.easeOut(duration: 0.15), value: lifted)
    .accessibilityElement(children: .contain)
    .accessibilityAction(named: "Remove", remove)
  }

  private func action(
    _ icon: ImageResource, label: LocalizedStringKey, primary: Bool = false, disabled: Bool = false,
    run: @escaping () -> Void
  )
    -> some View
  {
    Button(action: run) {
      Image(icon: icon).font(Typography.icon(16))
        .foregroundStyle(primary ? Palette.primaryInk : Palette.ink2)
        .frame(width: 30, height: 30)
        .background(primary ? Palette.primaryBg : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle().inset(by: -4))
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
    .accessibilityLabel(Text(label))
  }
}

/// Messages written while the computer is being reached again, each removable; they go in order
/// once it is back.
struct HeldMessages: View {
  let model: SessionModel

  var body: some View {
    ComposerTab {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(model.held) { message in
          HStack(spacing: 8) {
            Image(icon: .clock).font(Typography.icon(14)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: message.text.isEmpty ? (message.comments.first?.note ?? "") : message.text)
                .font(.system(size: 14.5)).foregroundStyle(Palette.ink).lineLimit(1)
              Text("Sends when it is back").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            Button {
              withAnimation(.easeOut(duration: 0.18)) { model.removeHeld(message) }
            } label: {
              Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
                .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove")
          }
        }
      }
    }
  }
}
