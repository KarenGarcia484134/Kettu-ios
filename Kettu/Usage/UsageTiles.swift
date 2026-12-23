import KettuKit
import SwiftUI

/// The two cards on top, each its part's answer in short and the switch to it.
struct UsageTiles: View {
  @Binding var part: UsagePart
  let tile: UsageTile?
  let reading: Bool
  let quota: QuotaBoard
  let displayMode: PlanLimitDisplayMode
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
    layout {
      card(.stats, icon: .chartLine, name: "Usage statistics") { stats }
      card(.quota, icon: .speed, name: "Plan quota") { plans }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.top, 8)
    .padding(.bottom, 14)
    .sensoryFeedback(.selection, trigger: part)
  }

  private func card<Content: View>(
    _ its: UsagePart, icon: ImageResource, name: LocalizedStringKey, @ViewBuilder content: () -> Content
  ) -> some View {
    let on = part == its
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    return Button {
      part = its
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Image(icon: icon).font(Typography.icon(16)).foregroundStyle(on ? Palette.ink : Palette.faint)
          Text(name).font(Typography.scaled(13.5, relativeTo: .footnote)).tracking(-0.14)
            .foregroundStyle(on ? Palette.ink : Palette.ink3).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(minHeight: 18)
        content()
      }
      .padding(EdgeInsets(top: 13, leading: 14, bottom: 12, trailing: 14))
      .frame(maxWidth: .infinity, minHeight: 170, maxHeight: .infinity, alignment: .topLeading)
      .background(on ? Palette.subtle : .clear, in: shape)
      .overlay { if !on { shape.strokeBorder(Palette.line, lineWidth: 1) } }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }

  // MARK: Statistics

  @ViewBuilder private var stats: some View {
    if let tile, tile.month > 0 || tile.today > 0 {
      HStack(spacing: 8) {
        number(UsageFormat.figure(Double(tile.today)))
        Text("today’s\ntokens").modifier(TileWords())
      }
      .frame(minHeight: 34)
      .padding(.top, 8)
      Group {
        if let cost = tile.cost {
          Text(
            "30d \(Text.figure(UsageFormat.figure(Double(tile.month)))) · \(Text.figure(UsageFormat.usd(cost)))")
        } else {
          Text("30d \(Text.figure(UsageFormat.figure(Double(tile.month))))")
        }
      }
      .modifier(TileFoot())
      Spacer(minLength: 8)
      UsageSpark(values: tile.spark)
    } else {
      (reading ? Text("Reading the logs…") : Text("No usage yet"))
        .font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
        .frame(minHeight: 34)
        .padding(.top, 8)
      Text("Last 30 days").modifier(TileFoot())
      Spacer(minLength: 8)
      UsageSpark(values: Array(repeating: 0, count: 30), current: false)
    }
  }

  /// A number whose unit is small: "105M". A script that puts more than a letter there keeps one
  /// size.
  private func number(_ text: String, color: Color = Palette.ink) -> some View {
    let unit = text.last.map { $0.isLetter ? String($0) : "" } ?? ""
    let digits = unit.isEmpty ? text : String(text.dropLast())
    let big = Text(verbatim: digits).font(Typography.scaled(29, .semibold, relativeTo: .title)).tracking(-1)
    let small = Text(verbatim: unit).font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
    return Text("\(big)\(small)").foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      .layoutPriority(1)
  }

  // MARK: Plan quota

  @ViewBuilder private var plans: some View {
    Group {
      switch quota.summary {
      case .none:
        Text("No plan accounts").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
      case .reading:
        Text("Reading…").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
      case .used(let count, _, _):
        HStack(spacing: 8) {
          number("\(count)", color: Palette.usageBad)
          (count == 1 ? Text("window used up") : Text("windows used up")).modifier(TileWords())
        }
      case .early(let count, _):
        HStack(spacing: 8) {
          number("\(count)", color: Palette.usageWarn)
          (count == 1 ? Text("window will run out early") : Text("windows will run out early")).modifier(TileWords())
        }
      case .fine:
        Text("All good").font(Typography.scaled(22, .semibold, relativeTo: .title2)).tracking(-0.66)
          .foregroundStyle(Palette.ink).lineLimit(1)
      }
    }
    .frame(minHeight: 34)
    .padding(.top, 8)
    Group {
      switch quota.summary {
      case .none: Text("Sign in with a plan")
      case .reading: Text(verbatim: " ")
      case .used(_, let early, let next?) where early > 0:
        Text("\(Text.figure("\(early)")) early · resets in \(Text.figure(UsageFormat.left(next - quota.now)))")
      case .used(_, _, let next?), .early(_, let next?):
        Text("Resets in \(Text.figure(UsageFormat.left(next - quota.now)))")
      case .used, .early: Text(verbatim: " ")
      case .fine(let tightest?):
        Text("Tightest window \(Text.figure(UsageFormat.wholePercent(Double(tightest))))")
      case .fine: Text("No window has started")
      }
    }
    .modifier(TileFoot())
    Spacer(minLength: 8)
    rings
  }

  private var rings: some View {
    ViewThatFits(in: .horizontal) {
      ForEach([8, 6, 4, 3], id: \.self) { count in
        if quota.rings.count > count {
          ringRow(Array(quota.rings.prefix(count - 1)), more: quota.rings.count - count + 1)
        } else {
          ringRow(quota.rings, more: 0)
        }
      }
    }
  }

  private func ringRow(_ rings: [QuotaBoard.Ring], more: Int) -> some View {
    HStack(alignment: .top, spacing: 5.6) {
      if rings.isEmpty {
        UsageRings(rings: [], mark: nil)
      }
      ForEach(rings) { ring in
        VStack(spacing: 2) {
          UsageRings(rings: ring.rings, mark: ring.agentId, showsRemaining: displayMode.showsRemaining)
          Text(verbatim: percent(ring)).font(Typography.scaled(11, relativeTo: .caption2)).monospacedDigit()
            .foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
        }
        .opacity(ring.state == .failed ? 0.45 : 1)
      }
      if more > 0 {
        Text(verbatim: "+\(more)").font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink3).frame(width: 34, height: 34)
      }
    }
    .accessibilityHidden(true)
  }

  private func percent(_ ring: QuotaBoard.Ring) -> String {
    if ring.rings.isEmpty { return ring.state == .reading ? "…" : "–" }
    let most = ring.rings.map(\.percent).max() ?? 0
    return "\(displayMode.shownPercent(usedPercent: most))%"
  }
}

/// The two gray lines beside a tile's number.
private struct TileWords: ViewModifier {
  func body(content: Content) -> some View {
    content.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(2).lineSpacing(-1)
      .minimumScaleFactor(0.8).multilineTextAlignment(.leading)
  }
}

private struct TileFoot: ViewModifier {
  func body(content: Content) -> some View {
    content.font(Typography.scaled(12.5, relativeTo: .caption)).tracking(-0.12).monospacedDigit()
      .foregroundStyle(Palette.ink3).lineLimit(1).minimumScaleFactor(0.75).padding(.top, 4)
  }
}

/// An account's windows as rings around its agent's mark, the longest window outermost.
struct UsageRings: View {
  let rings: [QuotaWindow]
  let mark: String?
  var showsRemaining = false

  var body: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      let line: CGFloat = 3
      // Nothing signed in keeps both rings empty; an account that has not reported keeps one.
      let shown: [QuotaWindow?] =
        rings.isEmpty ? Array(repeating: nil, count: mark == nil ? 2 : 1) : rings.prefix(3).map { $0 }
      for (index, window) in shown.enumerated() {
        let radius = (size.width - line) / 2 - CGFloat(index) * 4.4
        guard radius > 3 else { break }
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        context.stroke(
          Path {
            $0.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
          },
          with: .color(Palette.ringTrack), style: style)
        guard let window else { continue }
        let share = Double(showsRemaining ? 100 - window.percent : window.percent) / 100
        guard share > 0 else { continue }
        context.stroke(
          Path {
            $0.addArc(
              center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(share, 1)),
              clockwise: false)
          }, with: .color(Palette.quota(window.tone)), style: style)
      }
    }
    .frame(width: 34, height: 34)
    .overlay {
      if let mark {
        AgentMark(mark, size: 12)
      } else if !rings.isEmpty {
        Image(icon: .serverStack).font(.system(size: 11)).foregroundStyle(Palette.iconInk)
      }
    }
  }
}
