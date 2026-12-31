import KettuKit
import SwiftUI

/// The workflow a card would start, from its first step down to its last. Before it starts, a step the
/// workflow can do without has a cross that takes it out; it then stands as a small dashed chip in its
/// place, and a tap on that brings it back.
struct SuggestionSteps: View {
  let card: KettuKit.WorkflowSuggestion
  let cards: SuggestionCards
  @Environment(\.openInPlace) private var openInPlace

  var body: some View {
    let workflow = card.workflow
    let skipped = cards.skipped(card)
    let open = cards.canLeaveOut(card)
    VStack(spacing: 0) {
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        if index > 0 { SuggestionArrow() }
        if skipped.contains(step.id) {
          SuggestionLeftOut(name: workflow.shownName(step.id), enabled: open) {
            openInPlace { cards.leaveOut(step.id, of: card, false) }
          }
          .transition(.opacity)
        } else {
          SuggestionStep(
            step: step, index: index, name: workflow.shownName(step.id), agentId: index == 0 ? card.agentId : nil,
            line: line(step, index: index),
            leaveOut: open && workflow.canSkip(step.id, with: skipped)
              ? { openInPlace { cards.leaveOut(step.id, of: card, true) } } : nil
          )
          .transition(.opacity)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 14)
    .padding(.horizontal, 12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    .accessibilityElement(children: .contain)
  }

  private func line(_ step: WorkflowStep, index: Int) -> (text: String, you: Bool)? {
    let first = !card.workflow.steps.prefix(index).contains { $0.by == .you || $0.youReview }
    return WorkflowTiles.line(step, firstSeen: first, tools: card.tools)
  }
}

private struct SuggestionStep: View {
  let step: WorkflowStep
  let index: Int
  let name: String
  /// The agent that goes on with the first step.
  let agentId: String?
  let line: (text: String, you: Bool)?
  let leaveOut: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    HStack(spacing: 0) {
      HStack(alignment: .center, spacing: 10) {
        mark
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(index + 1, format: .number.precision(.integerLength(2...)))
              .threadFont(12, relativeTo: .caption)
              .monospacedDigit()
              .foregroundStyle(Palette.threadFaint)
              .accessibilityHidden(true)
            Text(verbatim: name)
              .threadFont(15, .medium, relativeTo: .subheadline)
              .foregroundStyle(Palette.threadInk)
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
          }
          if let line {
            Text(verbatim: line.text)
              .threadFont(12, relativeTo: .caption)
              .foregroundStyle(line.you ? Palette.warning : Palette.threadMuted)
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, 5)
      .accessibilityElement(children: .combine)
      if let leaveOut {
        Button(action: leaveOut) {
          Image(icon: .close)
            .font(Typography.icon(16))
            .foregroundStyle(Palette.threadFaint)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: LeaveOutWords.leaveOut(name)))
      }
    }
    .padding(.leading, 9)
    .padding(.trailing, leaveOut == nil ? 12 : 1)
    .frame(minHeight: 46)
    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 280)
    .raised(.card, in: shape)
    .overlay { if line?.you == true { shape.strokeBorder(Palette.limitWarn.opacity(0.55), lineWidth: 1) } }
  }

  private var mark: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return Group {
      if step.by == .you {
        Image(icon: .user).font(Typography.icon(15)).foregroundStyle(Palette.warning)
          .frame(width: 27, height: 27).background(Palette.warningTint, in: shape)
      } else if let agentId {
        AgentMark(agentId, size: 16).frame(width: 27, height: 27).background(Palette.subtle, in: shape)
      } else {
        Image(icon: .sparkles).font(Typography.icon(15)).foregroundStyle(Palette.violet)
          .frame(width: 27, height: 27).background(Palette.subtle, in: shape)
      }
    }
    .accessibilityHidden(true)
  }
}

/// A step taken out of a card: "~~Test~~ Left out  Bring back".
private struct SuggestionLeftOut: View {
  let name: String
  let enabled: Bool
  let bringBack: () -> Void

  var body: some View {
    Button(action: bringBack) {
      HStack(spacing: 8) {
        Text(verbatim: name).strikethrough(color: Palette.threadFaint)
        Text(verbatim: LeaveOutWords.leftOut).fixedSize()
        if enabled {
          Text(verbatim: LeaveOutWords.bringBack).fontWeight(.medium).foregroundStyle(Palette.primaryInk).fixedSize()
        }
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .lineLimit(1)
      .padding(.horizontal, 13)
      .frame(minHeight: 34)
      .overlay {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
      }
      // 34 points high, with a touch of 44.
      .contentShape(Rectangle().inset(by: -5))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: "\(name), \(LeaveOutWords.leftOut)"))
    .accessibilityHint(enabled ? Text(verbatim: LeaveOutWords.bringBack(name)) : Text(verbatim: ""))
    .accessibilityAddTraits(.isButton)
  }
}

/// The arrow from one step down to the next.
private struct SuggestionArrow: View {
  var body: some View {
    Canvas { context, size in
      let x = size.width / 2
      var line = Path()
      line.move(to: CGPoint(x: x, y: 0))
      line.addLine(to: CGPoint(x: x, y: size.height))
      line.move(to: CGPoint(x: x - 4.5, y: size.height - 5))
      line.addLine(to: CGPoint(x: x, y: size.height - 0.5))
      line.addLine(to: CGPoint(x: x + 4.5, y: size.height - 5))
      context.stroke(line, with: .color(Palette.lineStrong), lineWidth: 1.5)
    }
    .frame(width: 12, height: 17)
    .accessibilityHidden(true)
  }
}
