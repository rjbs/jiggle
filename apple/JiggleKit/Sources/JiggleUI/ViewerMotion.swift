import JiggleKit
import SwiftUI

/// Where the viewer is among its gestures.  It's an object, not state in
/// the viewer, so that a drag redraws only the views that move with it: the
/// viewer itself goes through every photo in the stack when it's redrawn.
@MainActor @Observable
final class ViewerMotion {
  /// Whether the photo is on its tile in the grid, as when the viewer has
  /// just opened, or is about to be gone.
  var landed = true
  /// The drag that's taking the photo away, if one is.
  var drag: Drag?
  /// How far up the details are, from 0 to 1.
  var reveal: CGFloat = 0
  /// Whether the details are open, or would be if a drag of them ended.
  var detailed = false
  /// Whether the controls are to be shown, when nothing else decides.
  var controls = true
  /// Whether the details are scrolled to their top, where a drag down is a
  /// drag of the details themselves.
  var detailsAtTop = true
  /// The photo that's zoomed in, by id, if one is.
  var zoomed: String?
  /// The video being played, if one is.
  let playback = VideoPlayback()
  /// The photo showing, for an external display to show too.
  var photo: Photo?
  /// Whether there's an external display to show it.
  var presenting = false

  struct Drag: Equatable {
    var start: CGPoint
    var translation: CGSize
  }

  static let settling = Animation.spring(duration: 0.35, bounce: 0.12)
  /// Without a bounce, which would show around the edges of the tile.
  static let landing = Animation.spring(duration: 0.32, bounce: 0)

  /// Whether the photo is on its way back to the grid, or being dragged
  /// there.
  var isLeaving: Bool { landed || drag != nil }

  func setDetailed(_ open: Bool) {
    withAnimation(Self.settling) {
      detailed = open
      reveal = open ? 1 : 0
      if !open { detailsAtTop = true }
    }
  }

  /// What a tap on the photo does: shows the controls or hides them, or
  /// puts the details away.
  func tapped() {
    if detailed { setDetailed(false) } else { controls.toggle() }
  }
}

/// Where the grid has drawn its tiles, and the images in them, for the
/// viewer to lift a photo from its tile and put it back.  Only tiles near
/// the screen are in it.  It isn't observed: it changes with every frame
/// that the grid scrolls, and is read only as the viewer opens and closes.
@MainActor
final class Tiles {
  /// In the window's coordinates.
  var frames: [String: CGRect] = [:]
  var images: [String: CGImage] = [:]

  func forget(_ id: String) {
    frames[id] = nil
    images[id] = nil
  }
}

#if os(iOS)
import UIKit

/// A one-finger drag that's up or down, not sideways.  Scroll views under
/// it wait to see whether it wants the drag: if it does, they don't scroll,
/// and if it doesn't, they do as they would have without it.
struct VerticalDrag: UIGestureRecognizerRepresentable {
  /// A drag so far, in the window's coordinates, and in points a second.
  struct Value {
    var start: CGPoint
    var translation: CGSize
    var velocity: CGPoint
  }

  enum Phase {
    case began, changed, ended, cancelled
  }

  /// Whether to take a drag that's starting up or down.
  let wants: (Value) -> Bool
  let action: (Phase, Value) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
    Coordinator(wants: wants)
  }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }

  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
    context.coordinator.wants = wants
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    let value = Value(pan)
    switch pan.state {
    case .began: action(.began, value)
    case .changed: action(.changed, value)
    case .ended: action(.ended, value)
    case .cancelled, .failed: action(.cancelled, value)
    default: break
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var wants: (Value) -> Bool

    init(wants: @escaping (Value) -> Bool) {
      self.wants = wants
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
      let value = Value(pan)
      return abs(value.velocity.y) > abs(value.velocity.x) && wants(value)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
      other is UIPanGestureRecognizer && other.view is UIScrollView
    }
  }
}

extension VerticalDrag.Value {
  @MainActor
  init(_ pan: UIPanGestureRecognizer) {
    let translation = pan.translation(in: nil)
    let location = pan.location(in: nil)
    start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
    self.translation = CGSize(width: translation.x, height: translation.y)
    velocity = pan.velocity(in: nil)
  }
}
#endif
