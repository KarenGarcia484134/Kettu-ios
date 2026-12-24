import KettuKit
import SwiftUI

/// Marks where a card shows what its request asks for, so the line above the composer can tell
/// whether that is on screen as Allow is tapped. It is asked only then, so scrolling costs nothing.
struct AskedSpot: UIViewRepresentable {
  let requestId: String?

  /// Whether a card of the request shows most of it; nil when no card can tell.
  @MainActor static func isShown(_ requestId: String?) -> Bool? {
    guard let requestId else { return nil }
    let answers = Spot.all.allObjects.filter { $0.requestId == requestId }.compactMap(\.isMostlyShown)
    return answers.isEmpty ? nil : answers.contains(true)
  }

  func makeUIView(context: Context) -> Spot {
    let spot = Spot()
    spot.isUserInteractionEnabled = false
    spot.requestId = requestId
    Spot.all.add(spot)
    return spot
  }

  func updateUIView(_ spot: Spot, context: Context) { spot.requestId = requestId }

  final class Spot: UIView {
    static let all = NSHashTable<Spot>.weakObjects()
    var requestId: String?

    /// Measured against every list it scrolls in, without what lies under their bars. A row that a
    /// list keeps for later is hidden or in no window.
    var isMostlyShown: Bool? {
      guard let window else { return nil }
      let own = convert(bounds, to: window)
      var room = window.bounds
      var scrolls = false
      var above: UIView? = self
      while let view = above {
        if view.isHidden || view.alpha < 0.01 { return nil }
        if let list = view as? UIScrollView {
          scrolls = true
          room = room.intersection(list.convert(list.bounds.inset(by: list.adjustedContentInset), to: window))
        }
        above = view.superview
      }
      guard scrolls, !room.isNull else { return nil }
      return AskedSubject.isMostlyShown(
        top: own.minY, bottom: own.maxY, roomTop: room.minY, roomBottom: room.maxY)
    }
  }
}
