import CoreGraphics

/// Where the viewer draws a photo, as a change from where it rests, which
/// is as large as it fits and in the middle of its page: scaled about the
/// page's center, and then moved.
public struct PhotoPlacement: Equatable, Sendable {
  public var scale: CGFloat
  public var offset: CGSize

  public static let rest = PhotoPlacement(scale: 1, offset: .zero)

  public init(scale: CGFloat, offset: CGSize) {
    self.scale = scale
    self.offset = offset
  }
}

/// The arithmetic of the viewer's gestures: where a photo goes as it's
/// dragged away, back to its tile in the grid, or up to make room for its
/// details, and what happens when it's let go.
public struct ViewerLayout: Equatable, Sendable {
  /// The size of a page, which is the whole screen.
  public var page: CGSize
  /// How much of the top of the page is the status bar's.
  public var topInset: CGFloat

  public init(page: CGSize, topInset: CGFloat) {
    self.page = page
    self.topInset = topInset
  }

  /// How much of the bottom of the page the details take, once they're all
  /// the way up.
  public var detailsHeight: CGFloat { (page.height * 0.55).rounded() }

  /// The size of a photo at rest.
  public func fitted(aspectRatio: CGFloat) -> CGSize {
    guard page.width > 0, page.height > 0, aspectRatio > 0 else { return .zero }
    return aspectRatio > page.width / page.height
      ? CGSize(width: page.width, height: page.width / aspectRatio)
      : CGSize(width: page.height * aspectRatio, height: page.height)
  }

  /// A photo making room for its details, which are up by `reveal`, from 0
  /// to 1.  It stays the size it was.  At 1, one that fits above them,
  /// below the status bar, is in the middle there.  A taller one is cropped,
  /// as in the Photos app: it shows its middle, with its top off the page
  /// and its bottom behind the details.
  public func raised(aspectRatio: CGFloat, reveal: CGFloat) -> PhotoPlacement {
    let height = fitted(aspectRatio: aspectRatio).height
    let room = page.height - detailsHeight
    guard height > 0, room > 0 else { return .rest }
    // One that fits only if it goes under the status bar rests on the
    // details, so that a slightly taller photo is never put much higher.
    let top = height <= room - topInset
      ? topInset + (room - topInset - height) / 2
      : height <= room ? room - height : (room - height) / 2
    let atRest = (page.height - height) / 2
    return PhotoPlacement(scale: 1, offset: CGSize(width: 0, height: (top - atRest) * reveal))
  }

  /// A photo being dragged away: it follows the finger, shrinking as it
  /// goes down, with the spot that was touched kept under the finger.
  public func dragged(from start: CGPoint, by translation: CGSize) -> PhotoPlacement {
    guard page.height > 0 else { return .rest }
    let scale = 1 - 0.5 * min(1, max(0, translation.height / (page.height * 0.6)))
    return PhotoPlacement(scale: scale, offset: CGSize(
      width: translation.width + (start.x - page.width / 2) * (1 - scale),
      height: translation.height + (start.y - page.height / 2) * (1 - scale)
    ))
  }

  /// How much of the black behind the photo is left, from 1 to 0, when the
  /// photo has been dragged this far: what's behind it shows through.
  public func backdrop(draggedBy translation: CGSize) -> CGFloat {
    guard page.height > 0 else { return 1 }
    return 1 - min(1, max(0, translation.height / (page.height * 0.35)))
  }

  /// A photo exactly over a tile that shows it, whose frame is given in
  /// the page's coordinates.
  public func covering(_ tile: CGRect, aspectRatio: CGFloat) -> PhotoPlacement {
    let size = fitted(aspectRatio: aspectRatio)
    guard size.width > 0 else { return .rest }
    return PhotoPlacement(scale: tile.width / size.width, offset: CGSize(
      width: tile.midX - page.width / 2,
      height: tile.midY - page.height / 2
    ))
  }

  /// Whether a photo let go of here, moving this fast in points a second,
  /// goes back to the grid.  A short flick does it, and so does a long slow
  /// drag, but not one that's turned back up.
  public func dismisses(draggedBy translation: CGFloat, velocity: CGFloat) -> Bool {
    Self.projected(translation, velocity) > 100
  }

  /// How far up the details are once dragged this far from where they
  /// were, `start`, which is 0 or 1.
  public func reveal(from start: CGFloat, draggedBy translation: CGFloat) -> CGFloat {
    guard detailsHeight > 0 else { return start }
    return min(1, max(0, start - translation / detailsHeight))
  }

  /// Whether details let go of here end up open.  It takes a quarter of the
  /// way, or a flick, to change what they were.
  public func opensDetails(from start: CGFloat, draggedBy translation: CGFloat, velocity: CGFloat) -> Bool {
    reveal(from: start, draggedBy: Self.projected(translation, velocity)) > (start > 0.5 ? 0.75 : 0.25)
  }

  /// Where a drag would end up if it slowed to a stop from here.
  private static func projected(_ translation: CGFloat, _ velocity: CGFloat) -> CGFloat {
    translation + velocity * 0.15
  }
}
