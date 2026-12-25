#if os(iOS)
import SwiftUI
import UIKit

/// A photo as large as it fits, which a pinch zooms into and a drag then
/// pans around, and a double tap zooms into at a point, or back out.
///
/// It's a zooming `UIScrollView` inside the viewer's paging one, as in
/// Apple's PhotoScroller: while the photo is zoomed, a drag pans it, and
/// one that starts at its edge goes on to the next photo.
struct ZoomableImage: UIViewRepresentable {
  let image: CGImage
  /// Whether this is the photo showing.  One that isn't is put back to
  /// fit, so it's never still zoomed when it's come back to.
  let isCurrent: Bool
  /// Whether the photo can be zoomed just now.  When it can't, it's put
  /// back to fit.
  var canZoom = true
  /// Told whether the photo is zoomed in, whenever that changes.
  var zoomChanged: (Bool) -> Void = { _ in }
  /// Called for a single tap, once it's sure not to be a double one.
  var tapped: () -> Void = {}

  func makeUIView(context: Context) -> ZoomView {
    ZoomView()
  }

  func updateUIView(_ view: ZoomView, context: Context) {
    view.zoomChanged = zoomChanged
    view.tapped = tapped
    view.show(image)
    view.canZoom = canZoom
    if !isCurrent || !canZoom { view.unzoom(animated: isCurrent) }
  }
}

final class ZoomView: UIScrollView, UIScrollViewDelegate {
  private let imageView = UIImageView()
  /// The bounds the photo was last fitted to, to fit it again only when
  /// they change, as on rotation.
  private var fittedTo: CGSize = .zero
  private var aspect: CGFloat?
  private var zoomed = false
  private let doubleTap = UITapGestureRecognizer()
  var zoomChanged: (Bool) -> Void = { _ in }
  var tapped: () -> Void = {}
  var canZoom = true {
    didSet {
      guard canZoom != oldValue else { return }
      pinchGestureRecognizer?.isEnabled = canZoom
      doubleTap.isEnabled = canZoom
    }
  }

  /// How far a double tap zooms in.
  static let doubleTapScale: CGFloat = 2.5

  init() {
    super.init(frame: .zero)
    delegate = self
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    decelerationRate = .fast
    minimumZoomScale = 1
    // The viewer draws the 2048-pixel rendition, which a phone shows at
    // about its own pixels when it fits; past four times that, it's mush.
    maximumZoomScale = 4
    addSubview(imageView)

    doubleTap.addTarget(self, action: #selector(doubleTapped))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)

    let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
    singleTap.require(toFail: doubleTap)
    addGestureRecognizer(singleTap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  /// Shows an image.  The viewer shows the grid image first and then a
  /// larger one, both of the same photo, so a new image of the same shape
  /// replaces the old where it is, zoomed or not.
  func show(_ image: CGImage) {
    guard imageView.image?.cgImage !== image else { return }
    imageView.image = UIImage(cgImage: image)
    let newAspect = CGFloat(image.width) / CGFloat(image.height)
    if let aspect, abs(aspect - newAspect) < 0.01 { return }
    aspect = newAspect
    fit()
  }

  func unzoom(animated: Bool) {
    guard zoomScale != minimumZoomScale else { return }
    setZoomScale(minimumZoomScale, animated: animated)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != fittedTo { fit() }
  }

  /// Sizes the image to fit the bounds, unzoomed, and centers it.
  private func fit() {
    fittedTo = bounds.size
    zoomScale = minimumZoomScale
    guard let aspect, bounds.width > 0, bounds.height > 0 else { return }
    let size = aspect > bounds.width / bounds.height
      ? CGSize(width: bounds.width, height: bounds.width / aspect)
      : CGSize(width: bounds.height * aspect, height: bounds.height)
    imageView.frame = CGRect(origin: .zero, size: size)
    contentSize = size
    center()
  }

  /// Insets the image so that it sits in the middle of the bounds along
  /// whichever side it doesn't fill.  The insets are made only of the
  /// space left over, so where the image is larger than the bounds there's
  /// none, and it pans edge to edge.
  private func center() {
    let size = imageView.frame.size
    let x = max(0, (bounds.width - size.width) / 2)
    let y = max(0, (bounds.height - size.height) / 2)
    contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
  }

  @objc private func singleTapped(_ tap: UITapGestureRecognizer) {
    tapped()
  }

  @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
    if zoomScale > minimumZoomScale {
      unzoom(animated: true)
      return
    }
    let point = tap.location(in: imageView)
    let scale = min(maximumZoomScale, Self.doubleTapScale)
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    zoom(to: rect, animated: true)
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? {
    imageView
  }

  func scrollViewDidZoom(_ scrollView: UIScrollView) {
    center()
    let nowZoomed = zoomScale > minimumZoomScale + 0.01
    if nowZoomed != zoomed {
      zoomed = nowZoomed
      // This can happen while SwiftUI is updating the view, when the viewer
      // moves off a zoomed photo, and SwiftUI's state mustn't change then.
      DispatchQueue.main.async { [zoomChanged] in zoomChanged(nowZoomed) }
    }
  }
}
#endif
