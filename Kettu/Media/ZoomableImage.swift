import SwiftUI
import UIKit

/// A picture that fits the space and zooms with a pinch or a double tap, panning when zoomed:
/// the system scroll view's own zooming.
struct ZoomableImage: UIViewRepresentable {
  let image: UIImage
  let label: String
  /// A zoom asked for by buttons beside the picture, done once per new value.
  var command: ZoomCommand?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeUIView(context: Context) -> ZoomingScrollView { ZoomingScrollView() }

  func updateUIView(_ view: ZoomingScrollView, context: Context) {
    view.show(image, label: label)
    view.animates = !reduceMotion
    if let command, command.id != view.lastCommand {
      view.lastCommand = command.id
      view.perform(command.action)
    }
  }
}

/// A zoom a button asks a zoomable picture for.
struct ZoomCommand: Equatable {
  enum Action { case zoomIn, zoomOut, fit }

  let id = UUID()
  let action: Action
}

final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
  private let imageView = UIImageView()
  private var fittedFor: CGSize = .zero
  var animates = true
  var lastCommand: UUID?

  init() {
    super.init(frame: .zero)
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 4
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    decelerationRate = .fast
    imageView.isAccessibilityElement = true
    imageView.accessibilityTraits = .image
    addSubview(imageView)
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomOnDoubleTap))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func show(_ image: UIImage, label: String) {
    imageView.accessibilityLabel = label
    guard imageView.image !== image else { return }
    imageView.image = image
    zoomScale = 1
    fittedFor = .zero
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // The fitted size is laid out once per size at the unzoomed scale; zooming scales it.
    if zoomScale == minimumZoomScale, fittedFor != bounds.size, let image = imageView.image, image.size.width > 0,
      image.size.height > 0
    {
      let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
      imageView.frame = CGRect(
        origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
      contentSize = imageView.frame.size
      fittedFor = bounds.size
    }
    center()
  }

  // At the fitted size there is nothing to pan, so a drag goes to the pages and to the viewer's
  // swipe down, which this scroll view would otherwise take.
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === panGestureRecognizer && zoomScale <= minimumZoomScale { return false }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

  func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

  private func center() {
    let x = max(0, (bounds.width - contentSize.width) / 2)
    let y = max(0, (bounds.height - contentSize.height) / 2)
    contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
  }

  func perform(_ action: ZoomCommand.Action) {
    switch action {
    case .zoomIn: setZoomScale(min(maximumZoomScale, zoomScale * 1.5), animated: animates)
    case .zoomOut: setZoomScale(max(minimumZoomScale, zoomScale / 1.5), animated: animates)
    case .fit: setZoomScale(minimumZoomScale, animated: animates)
    }
  }

  @objc private func zoomOnDoubleTap(_ gesture: UITapGestureRecognizer) {
    if zoomScale > minimumZoomScale {
      setZoomScale(minimumZoomScale, animated: animates)
      return
    }
    let point = gesture.location(in: imageView)
    let scale = min(maximumZoomScale, 2.5)
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    zoom(
      to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size),
      animated: animates)
  }
}
