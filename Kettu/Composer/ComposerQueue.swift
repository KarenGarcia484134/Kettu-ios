import KettuKit
import SwiftUI

/// Messages sent while a turn runs, queued over the composer. Folded, each of the first three is a
/// row that goes back into the box or leaves; a tap or an upward drag unfolds the panel, whose rows
/// also send now, and Done or a downward drag folds it. The host keeps the queue's order, so rows are not reordered here.
struct ComposerQueue: View {
  let model: SessionModel
  let queue: [QueuedPrompt]
  let paused: Bool
  let running: Bool
  @Binding var open: Bool
  @State private var selected: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

  // MARK: Folded

  /// The first three messages, one row each with Edit and Remove; a tap or an upward drag opens the
  /// panel, which also sends one now.
  private var folded: some View {
    VStack(spacing: 6) {
      if paused {
        HStack(spacing: 6) {
          Text("Paused").fontWeight(.medium).foregroundStyle(Palette.warning)
          Spacer()
          Button("Resume") { model.resumeQueue() }.fontWeight(.medium).foregroundStyle(Palette.control)
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
      }
      ForEach(Array(queue.prefix(3).enumerated()), id: \.element.id) { index, item in
        foldedRow(item, number: index + 1)
      }
      if queue.count > 3 {
        Button {
          open = true
        } label: {
          Text("\(queue.count - 3) more queued").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 18)
    .contentShape(Rectangle())
    .onTapGesture { open = true }
    .gesture(
      DragGesture(minimumDistance: 12).onEnded { drag in
        if drag.translation.height < -16 { open = true }
      }
    )
    .transition(.opacity)
    .accessibilityElement(children: .contain)
    .accessibilityHint("Shows the queued messages")
  }

  private func foldedRow(_ item: QueuedPrompt, number: Int) -> some View {
    HStack(spacing: 9) {
      Text(number, format: .number)
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Palette.ink3)
      Text(verbatim: item.comments.map { $0.text } ?? item.content.plainText)
        .font(.system(size: 14))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 4)
      if let from = item.from {
        Group {
          if let title = model.host.summary(from.sessionId)?.title ?? from.title {
            Text("From \(Text(verbatim: title))")
          } else {
            Text("From another session")
          }
        }
        .font(.system(size: 12))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .layoutPriority(-1)
      }
      Button {
        model.edit(item)
      } label: {
        Image(icon: .edit).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
          .frame(width: 28, height: 28).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Edit")
      Button {
        model.unqueue(item.id)
      } label: {
        Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
          .frame(width: 28, height: 28).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Remove")
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(minHeight: 36)
    .background(Palette.subtle, in: Capsule())
    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
  }

  // MARK: Unfolded

  private let panelShape = UnevenRoundedRectangle(topLeadingRadius: 15, topTrailingRadius: 15, style: .continuous)

  private var panel: some View {
    VStack(spacing: 2) {
      HStack(spacing: 6) {
        Text(paused ? "Paused" : "\(queue.count) queued")
        Spacer()
        if paused {
          Button("Resume") { model.resumeQueue() }
            .fontWeight(.medium)
            .foregroundStyle(Palette.control)
            .padding(.trailing, 10)
        }
        Button("Done") { open = false }
          .fontWeight(.medium)
          .foregroundStyle(Palette.control)
      }
      .font(.system(size: 12.5, weight: .semibold))
      .foregroundStyle(Palette.ink3)
      .buttonStyle(.plain)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      ForEach(Array(queue.enumerated()), id: \.element.id) { index, item in
        QueueRow(
          number: index + 1, item: item, host: model.host, lifted: (selected ?? queue.first?.id) == item.id,
          canSendNow: running && item.isSendable, sendingNow: model.isSendingQueuedNow,
          select: { selected = item.id }, sendNow: { model.sendNow(item.id) }, edit: { model.edit(item) },
          remove: { model.unqueue(item.id) })
      }
    }
    .padding(4)
    .background(Palette.card, in: panelShape)
    .overlay(panelShape.strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 20)
    .gesture(
      DragGesture(minimumDistance: 12).onEnded { drag in
        if drag.translation.height > 24 { open = false }
      }
    )
    .transition(
      reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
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
        Text(item.comments.map { $0.text } ?? item.content.plainText)
          .font(.system(size: 14.5))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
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
    .gesture(
      DragGesture(minimumDistance: 16)
        .onChanged { drag in
          if abs(drag.translation.width) > abs(drag.translation.height) { dragX = min(0, drag.translation.width) }
        }
        .onEnded { drag in
          if drag.translation.width < -90 {
            withAnimation(.easeOut(duration: 0.18)) { dragX = -400 }
            remove()
          } else {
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
