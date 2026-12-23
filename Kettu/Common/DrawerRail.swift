import KettuKit
import SwiftUI

/// One place in the column down the left of a drawer, such as an agent or a computer: a wash behind
/// the one looked at and a blue bar at the edge of the one in use. Looking at a place changes
/// nothing but what stands beside the column.
struct RailSlot<Mark: View>: View {
  /// Under the mark, where the mark alone does not tell the places apart.
  var name: String?
  let looked: Bool
  let using: Bool
  @ViewBuilder let mark: Mark

  /// How wide the column is, without and with names.
  static func width(named: Bool) -> CGFloat { named ? 72 : 54 }

  var body: some View {
    let named = name != nil
    VStack(spacing: 3) {
      mark
      if let name {
        ViewThatFits(in: .horizontal) {
          Text(verbatim: name).lineLimit(1)
          Text(verbatim: name).lineLimit(2).multilineTextAlignment(.center)
        }
        .font(Typography.scaled(10, .medium, relativeTo: .caption2, upTo: 13))
        .foregroundStyle(looked ? Palette.ink : Palette.ink3)
        .padding(.horizontal, 1)
      }
    }
    .padding(.vertical, named ? 6 : 0)
    .frame(width: named ? 64 : 42)
    .frame(minHeight: named ? 50 : 42)
    .background {
      if looked { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.07)) }
    }
    .padding(.vertical, 1)
    .frame(width: Self.width(named: named))
    .overlay(alignment: .leading) {
      if using {
        UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2).fill(Palette.control)
          .frame(width: 3, height: 18)
      }
    }
    .contentShape(Rectangle())
  }
}

extension View {
  /// A small dot on a corner of a mark in the column, cut out of it by a ring of the drawer's ground.
  func railDot(_ color: Color?, at corner: Alignment, x: CGFloat, y: CGFloat) -> some View {
    overlay(alignment: corner) {
      if let color {
        Circle().fill(color).frame(width: 7, height: 7)
          .background(Circle().fill(Palette.panel).frame(width: 10, height: 10))
          .offset(x: x, y: y)
      }
    }
  }
}

// MARK: - Computers

/// The computers down the left of a drawer that picks something on one of them. Give each
/// `ComputerSlot` its computer's id with `id`, and the one to have in view at first as `start`.
struct ComputerRail<Slots: View>: View {
  let start: String?
  @ViewBuilder let slots: Slots

  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(spacing: 3) { slots }
          .padding(.top, 16)
          .padding(.bottom, 10)
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize)
      .onAppear { if let start { reader.scrollTo(start) } }
    }
    .frame(width: RailSlot<EmptyView>.width(named: true))
  }
}

/// A computer in the column. Several computers often run the same system, so the name goes under
/// its mark.
struct ComputerSlot: View {
  let info: HostInfo
  let name: String
  let looked: Bool
  var using = false
  /// How it is while it cannot be reached, which dims it.
  var away: String?
  /// Marks a computer that runs short of something.
  var dot: Color?
  /// How many things are picked on it.
  var count = 0
  let look: () -> Void

  var body: some View {
    Button(action: look) {
      RailSlot(name: name, looked: looked, using: using) {
        HostIcon(info, size: 22, relativeTo: .callout).foregroundStyle(Palette.ink)
          .railDot(count == 0 ? dot : nil, at: .topTrailing, x: 2, y: -1)
          .overlay(alignment: .topTrailing) {
            if count > 0 {
              Text(count, format: .number)
                .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(Palette.control, in: Capsule())
                .fixedSize()
                .offset(x: 9, y: -5)
                .transition(.scale.combined(with: .opacity))
            }
          }
      }
      .opacity(away == nil || count > 0 ? 1 : 0.45)
      .animation(.snappy(duration: 0.18), value: count)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(verbatim: name))
    .accessibilityValue(
      Text(
        verbatim: [
          using ? String(localized: "In use") : nil, count > 0 ? String(localized: "\(count) selected") : nil, away,
        ].compactMap(\.self).joined(separator: ", "))
    )
    .accessibilityAddTraits(looked ? .isSelected : [])
  }
}

/// A computer's name over what a search found on it.
struct ComputerGroupHead: View {
  let info: HostInfo
  let name: String

  var body: some View {
    HStack(spacing: 6) {
      HostIcon(info, size: 13, relativeTo: .caption)
      Text(verbatim: name).lineLimit(1)
    }
    .font(Typography.scaled(12, .medium, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
    .padding(.top, 10)
    .padding(.bottom, 2)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// An icon button's face at the end of a drawer's head.
struct DrawerHeadIcon: View {
  let icon: ImageResource

  init(_ icon: ImageResource) { self.icon = icon }

  var body: some View {
    Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
      .frame(width: 42, height: 44)
      .contentShape(Rectangle())
  }
}
