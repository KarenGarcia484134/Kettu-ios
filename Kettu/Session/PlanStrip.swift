import KettuKit
import SwiftUI

extension PlanEntry {
  /// The step the plan is on: the one in progress, else the first still to do.
  var currentIndex: Int? {
    items.firstIndex { $0.status == .inProgress } ?? items.firstIndex { $0.status == .pending }
  }

  /// The step's number for "3/5": the current one, or the last once all are done.
  var stepNumber: Int { (currentIndex ?? items.count - 1) + 1 }
}

/// Opacity from 1 to 0.38 and back over 1.6 s.
struct Breathing: ViewModifier {
  let active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if active && !reduceMotion {
      // 限制呼吸动画帧率上限为 30fps，并在 Reduce Motion 开启时静态渲染
      TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
        let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
        content.opacity(0.69 + 0.31 * cos(t * 2 * .pi))
      }
    } else {
      content
    }
  }
}

/// The plan's strip, fixed under the title so it never covers the thread: the ring, which step
/// it is, 3/5, and the step itself. A tap opens the whole plan over it.
struct PlanStrip: View {
  let plan: PlanEntry
  let phase: PlanPhase
  @Binding var open: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let current = plan.currentIndex.map { plan.items[$0] } ?? plan.items.last
    Button {
      withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82)) {
        open.toggle()
      }
    } label: {
      HStack(spacing: 8) {
        PlanProgressRing(items: plan.items, phase: phase, size: 16)
        Text(verbatim: "\(plan.stepNumber)/\(plan.items.count)").monospacedDigit().foregroundStyle(Palette.ink3)
        if let current {
          Text(current.content)
            .fontWeight(.medium)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .contentTransition(.opacity)
        }
        Spacer(minLength: 0)
        Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
      }
      .font(.system(size: 14))
      .padding(.leading, 9)
      .padding(.trailing, 10)
      .frame(height: 36)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 16)
    .padding(.bottom, 6)
    // The thread passes under the bar, not around the strip.
    .background(Palette.app.ignoresSafeArea(edges: .top))
    .animation(.easeOut(duration: 0.2), value: plan.currentIndex)
    .accessibilityLabel(
      Text("Plan, step \(plan.stepNumber) of \(plan.items.count), \(current?.content ?? "")")
    )
    .accessibilityHint(open ? "Hides the plan" : "Shows the whole plan")
  }
}

/// The whole plan, opened over the strip: done steps checked in green and faint, the current one
/// with a blue ring, the rest open circles. A tap on its head or a swipe up closes it.
struct PlanListCard: View {
  let plan: PlanEntry
  let phase: PlanPhase
  var maxHeight: CGFloat? = nil
  let close: () -> Void
  @State private var drag: CGFloat = 0

  init(plan: PlanEntry, phase: PlanPhase, maxHeight: CGFloat? = nil, close: @escaping () -> Void) {
    self.plan = plan
    self.phase = phase
    self.maxHeight = maxHeight
    self.close = close
  }

  var body: some View {
    MenuCard(maxHeight: maxHeight, scrollToID: plan.currentIndex) {
      ForEach(Array(plan.items.enumerated()), id: \.offset) { index, item in
        let current = index == plan.currentIndex
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          StepMark(status: item.status, current: current, phase: phase)
            .frame(width: 18)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
          Text(item.content)
            .font(.system(size: 15, weight: current ? .medium : .regular))
            .foregroundStyle(
              item.status == .completed ? Palette.ink3 : current ? Palette.ink : Palette.ink2
            )
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .id(index)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(stepState(item.status, current: current)))
      }
    } header: {
      Button(action: close) {
        HStack(spacing: 8) {
          PlanProgressRing(items: plan.items, phase: phase, size: 16)
          Text(verbatim: "\(plan.stepNumber)/\(plan.items.count)").monospacedDigit().foregroundStyle(Palette.ink3)
          Text("Plan").fontWeight(.medium).foregroundStyle(Palette.ink)
          Spacer(minLength: 0)
          Image(icon: .chevronUp).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 8)
        .frame(height: 36)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Hide the plan")
      Divider().padding(.horizontal, 8).padding(.bottom, 4)
    }
    .padding(.horizontal, 16)
    .offset(y: drag)
    .gesture(
      DragGesture(minimumDistance: 6)
        .onChanged { value in
          let y = value.translation.height
          // Up follows the finger; down meets resistance.
          drag = y < 0 ? y : y * 0.25
        }
        .onEnded { value in
          if value.translation.height < -36 || value.predictedEndTranslation.height < -90 {
            close()
          } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { drag = 0 }
          }
        }
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Plan")
    .accessibilityAction(.escape, close)
  }

  private func stepState(_ status: PlanItem.Status, current: Bool) -> String {
    if status == .completed { return String(localized: "Done") }
    return current ? String(localized: "Current step") : String(localized: "To do")
  }
}

private struct StepMark: View {
  let status: PlanItem.Status
  let current: Bool
  let phase: PlanPhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if status == .completed {
      Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.ok)
    } else if current {
      let color = phase == .ended ? Palette.ink3 : Palette.control
      ZStack {
        Circle().stroke(color.opacity(0.22), lineWidth: 2.5)
        Circle().trim(from: 0, to: 0.6).stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
      .frame(width: 15, height: 15)
      .modifier(Breathing(active: phase == .running && !reduceMotion))
    } else {
      Circle().strokeBorder(Palette.faint, lineWidth: 1.4).frame(width: 16, height: 16)
    }
  }
}
