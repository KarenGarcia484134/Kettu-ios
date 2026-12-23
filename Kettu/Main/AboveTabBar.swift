import KettuKit
import SwiftUI

/// Where the bars at the bottom of each tab's root begin, so what floats over them moves with them:
/// the tab bar folds as the list scrolls and takes the request bar into its own row, which moves
/// their top without changing the request bar's height.
@Observable
final class BottomBars {
  /// The bottom of the window's safe area, in the window.
  fileprivate var floor: CGFloat = 0
  /// Where each tab root's own content ends, over the tab bar and the request bar. A tab out of
  /// sight keeps its last one, so each has its own.
  fileprivate var tops: [AppSection: CGFloat] = [:]
  /// The bars last went down, which the system does slower than it brings them back.
  fileprivate var folding = false

  /// How far the bars reach up from the bottom of the safe area on a tab's root.
  fileprivate func height(_ section: AppSection) -> CGFloat {
    GeometrySafety.nonNegativeFinite(floor - (tops[section] ?? floor))
  }

  /// Takes a measured edge, ignoring the fractions a redraw jitters by.
  fileprivate func setTop(_ y: CGFloat, of section: AppSection) {
    let old = tops[section] ?? 0
    guard abs(old - y) > 0.5 else { return }
    folding = y > old
    tops[section] = y
  }

  fileprivate func setFloor(_ y: CGFloat) {
    if abs(floor - y) > 0.5 { floor = y }
  }
}

private struct AboveTabBar: ViewModifier {
  let otherwise: CGFloat
  @Environment(AppModel.self) private var app
  @Environment(BottomBars.self) private var bars: BottomBars?

  func body(content: Content) -> some View {
    let room = app.tabRootInFront ? (bars?.height(app.section) ?? 0) + 12 : otherwise
    // The springs the system folds and unfolds the tab bar with, so the two move as one.
    let spring: Animation =
      bars?.folding == true
      ? .spring(response: 0.42, dampingFraction: 0.76) : .spring(response: 0.3, dampingFraction: 0.74)
    content
      .padding(.bottom, room)
      .animation(spring, value: room)
  }
}

private struct TabRootBottom: ViewModifier {
  let section: AppSection
  @Environment(BottomBars.self) private var bars: BottomBars?

  func body(content: Content) -> some View {
    content.onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .global).maxY
    } action: {
      bars?.setTop($0, of: section)
    }
  }
}

extension View {
  /// Keeps this, at the bottom of the window, right above the tab bar and the request bar while a
  /// tab's root is in front, and `otherwise` above the bottom edge on every other page.
  func aboveTabBar(otherwise: CGFloat) -> some View {
    modifier(AboveTabBar(otherwise: otherwise))
  }

  /// Measures where the bars at the bottom of this tab root begin.
  func measuresTabBar(_ section: AppSection) -> some View {
    modifier(TabRootBottom(section: section))
  }

  /// Measures the bottom of the window, which what floats over the bars stands on.
  func measuresWindowBottom(_ bars: BottomBars) -> some View {
    onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .global).maxY
    } action: {
      bars.setFloor($0)
    }
  }
}
